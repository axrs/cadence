/// The kinds of issues: the sealed `IssueKind` root, `IssueInfo`, `DomainIssue` and the framework kinds.
library;

import 'checked.dart';
import 'issue_path.dart';

part 'kinds/http_kinds.dart';
part 'kinds/input_kinds.dart';
part 'kinds/system_kinds.dart';

/// Whether the client can see an issue.
enum Visibility {
  /// The client sees the issue in the problem details.
  public,

  /// Only the logs show the issue. The client sees one generic `cadence.internal` issue with the status 500.
  internal,
}

/// The public description of a kind of issue: the code, the status and the function that makes the kind again.
///
/// Each kind has a `static const info`. An endpoint lists the kinds that it can return by their [IssueInfo], and a
/// client uses the same values to read the issues in a problem response.
///
/// ```dart
/// static const info = IssueInfo<SkuTaken>('shop.sku_taken', status: 409, fromParams: SkuTaken.fromParams);
/// ```
final class IssueInfo<K extends IssueKind> {
  /// Makes the description of the kind [K] with the code [code] and the status [status].
  const IssueInfo(this.code, {required this.status, this.fromParams});

  /// The stable code of the kind, for example `cadence.not_found` or `shop.sku_taken`.
  ///
  /// Put the code in a namespace: `cadence.` is for the framework, and an app uses its own prefix.
  final String code;

  /// The HTTP status that the kind gives when it is the only issue, for example 404.
  final int status;

  /// Makes the kind again from its params, or `null` if a client cannot make the kind again.
  ///
  /// A client uses this function to change the params of a problem response back into a typed kind.
  final Checked<K> Function(Map<String, Object?> params)? fromParams;

  @override
  String toString() => 'IssueInfo($code, $status)';
}

/// The kind of an issue: what is wrong, with its typed params.
///
/// The kinds of the framework are a closed set. An app adds its own kinds as subclasses of [DomainIssue]. A switch
/// on [IssueKind] must have a `DomainIssue()` case.
sealed class IssueKind {
  /// Makes a kind.
  const IssueKind();

  /// The public description of this kind. Return the `static const info` of the class.
  ///
  /// The name is not `info`, because Dart does not let a class have a static member and an instance member with
  /// the same name.
  IssueInfo<IssueKind> get descriptor;

  /// The stable code of this kind. The default comes from [descriptor].
  String get code => descriptor.code;

  /// The HTTP status of this kind. The default comes from [descriptor].
  int get status => descriptor.status;

  /// The source of an issue of this kind when the issue does not give a source or a source root.
  IssueSource get defaultSource;

  /// Whether the client can see an issue of this kind. The default is [Visibility.public].
  Visibility get visibility => Visibility.public;

  /// The structured values of this kind. The problem details contain them.
  ///
  /// Do not put secrets or personal data in the params of a public kind. The client sees them.
  Map<String, Object?> get params;

  @override
  String toString() => code;
}

/// The base class for the issue kinds of an app.
///
/// A domain kind is a part of the public contract, so a client can switch on its code. Give each kind a
/// `static const info` and return it from [descriptor].
///
/// ```dart
/// final class SkuTaken extends DomainIssue {
///   const SkuTaken(this.sku);
///   final String sku;
///
///   static const info = IssueInfo<SkuTaken>('shop.sku_taken', status: 409);
///
///   @override
///   IssueInfo<SkuTaken> get descriptor => SkuTaken.info;
///
///   @override
///   Map<String, Object?> get params => {'sku': sku};
/// }
/// ```
abstract base class DomainIssue extends IssueKind {
  /// Makes a domain kind.
  const DomainIssue();

  /// The default source of a domain kind is [IssueSource.resource]. Override it if a different source applies.
  @override
  IssueSource get defaultSource => IssueSource.resource;
}

/// An exception that the code did not expect. The safety net and `Checked.guard` make this kind.
///
/// This kind is [Visibility.internal]. The client sees only a generic 500. The logs show the [error] and the
/// [stackTrace].
final class Unexpected extends IssueKind {
  /// Makes the kind for the exception [error] with its [stackTrace].
  const Unexpected(this.error, [this.stackTrace]);

  /// The public description of this kind. A client cannot make this kind again from its params.
  static const info = IssueInfo<Unexpected>('cadence.unexpected', status: 500);

  /// The exception or error that the code threw.
  final Object error;

  /// The stack trace of the [error], or `null` if it is not known.
  final StackTrace? stackTrace;

  @override
  IssueInfo<Unexpected> get descriptor => Unexpected.info;

  @override
  IssueSource get defaultSource => IssueSource.internal;

  @override
  Visibility get visibility => Visibility.internal;

  /// Always empty. Do not put the error in the params, because it can contain secrets.
  @override
  Map<String, Object?> get params => const {};
}
